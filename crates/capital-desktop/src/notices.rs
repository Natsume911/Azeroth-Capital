//! What is news among the alerts of now, for the system's notifications: the
//! same rule as the Mac app's (`Notices` in Support/Rules.swift).

use capital_ffi::AlertItem;
use std::collections::{HashMap, HashSet};

/// More than this many at once are the first ones and how many are left.
const MOST: usize = 3;

/// The same alert from one look to the next: the player's own auctions by
/// their price, the rest by the item alone (a bargain's price moves every
/// hour; so do the words, which name hours).
fn key(a: &AlertItem) -> String {
    let what = a.item_id.map_or_else(|| a.title.clone(), |i| i.to_string());
    if a.kind == "sold" || a.kind == "undercut" {
        format!("{}|{what}|{}", a.kind, a.price.unwrap_or(0))
    } else {
        format!("{}|{what}", a.kind)
    }
}

/// What to notify of `alerts`, the most important first, with how many more
/// there are; and what to remember for the next look. `told`: the ones
/// already notified. One that is gone is forgotten, so it is news again when
/// it comes back; two of the same item at once are two.
pub fn news<'a>(alerts: &'a [AlertItem], told: &HashSet<String>) -> (Vec<&'a AlertItem>, usize, HashSet<String>) {
    let mut current: Vec<&AlertItem> = alerts.iter().filter(|a| a.severity >= 2).collect();
    current.sort_by_key(|a| std::cmp::Reverse(a.severity));
    let mut seen: HashMap<String, usize> = HashMap::new();
    let mut now = HashSet::new();
    let mut fresh = Vec::new();
    for a in current {
        let count = seen.entry(key(a)).or_insert(0);
        *count += 1;
        let k = format!("{}#{count}", key(a));
        if !told.contains(&k) {
            fresh.push(a);
        }
        now.insert(k);
    }
    if fresh.len() <= MOST {
        return (fresh, 0, now);
    }
    let more = fresh.len() - (MOST - 1);
    fresh.truncate(MOST - 1);
    (fresh, more, now)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn alert(kind: &str, item: u32, price: i64, severity: u8) -> AlertItem {
        AlertItem { kind: kind.into(), item_id: Some(item), title: format!("{kind} {item}"), detail: String::new(), price: Some(price), reference: None, severity }
    }

    #[test]
    fn an_alert_is_news_once_and_again_when_it_comes_back() {
        let sold = alert("sold", 1, 100, 2);
        let (first, more, told) = news(std::slice::from_ref(&sold), &HashSet::new());
        assert_eq!((first.len(), more), (1, 0));
        // Still there at the next look, whatever its words say now.
        let again = AlertItem { title: "in other words".into(), ..sold.clone() };
        assert!(news(&[again], &told).0.is_empty());
        // Gone, then back: news again.
        let (_, _, told) = news(&[], &told);
        assert!(told.is_empty());
        assert_eq!(news(&[sold], &told).0.len(), 1);
    }

    #[test]
    fn two_auctions_of_one_item_are_two_and_a_bargain_whose_price_moves_is_one() {
        let told = news(&[alert("undercut", 1, 100, 2), alert("deal", 2, 50, 2)], &HashSet::new()).2;
        let list = [alert("undercut", 1, 100, 2), alert("undercut", 1, 90, 2), alert("deal", 2, 45, 2)];
        let (fresh, _, _) = news(&list, &told);
        assert_eq!(fresh.iter().map(|a| a.price).collect::<Vec<_>>(), vec![Some(90)]);
        // At the same price too.
        let list = [alert("sold", 3, 10, 2), alert("sold", 3, 10, 2)];
        assert_eq!(news(&list, &HashSet::new()).0.len(), 2);
    }

    #[test]
    fn more_than_three_are_two_and_a_count_the_most_important_first() {
        let list: Vec<AlertItem> = (1..=5).map(|i| alert("sold", i, 10, if i == 5 { 3 } else { 2 })).chain([alert("info", 9, 1, 1)]).collect();
        let (fresh, more, told) = news(&list, &HashSet::new());
        assert_eq!(fresh.iter().map(|a| a.item_id.unwrap()).collect::<Vec<_>>(), vec![5, 1]);
        assert_eq!((more, told.len()), (3, 5));
        assert_eq!(news(&list[..3], &HashSet::new()).1, 0);
    }
}
