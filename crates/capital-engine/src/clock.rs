//! The hours the player reads: the computer's own time zone, told by the app
//! at start (the engine keeps every date in UTC and asks nobody for the zone).
//! Without it (the command line, the tests) an hour is written with "UTC".

use std::sync::RwLock;

use capital_core::{Timestamp, DAY};

/// The time zone as stretches of a fixed offset: from `at`, `seconds` east of
/// UTC. Summer time is two stretches; an hour before the first takes the
/// first.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LocalClock(Vec<(Timestamp, i32)>);

static CLOCK: RwLock<LocalClock> = RwLock::new(LocalClock(Vec::new()));

impl LocalClock {
    /// `None` when a stretch is no time zone's (over 26 hours from UTC, the
    /// most the world has with room to spare, or none at all).
    pub fn new(mut stretches: Vec<(Timestamp, i32)>) -> Option<Self> {
        if stretches.is_empty() || stretches.len() > 64 || stretches.iter().any(|(_, s)| s.abs() > 26 * 3_600) {
            return None;
        }
        stretches.sort_unstable();
        Some(LocalClock(stretches))
    }

    /// The moment as if it were UTC: its day and its hour are the player's.
    pub fn local(&self, at: Timestamp) -> Timestamp {
        let i = self.0.partition_point(|(from, _)| *from <= at);
        at + self.0.get(i.saturating_sub(1)).map_or(0, |(_, s)| i64::from(*s))
    }

    /// `05:00` where the player is, `04:00 UTC` when the zone is not known.
    pub fn hour(&self, at: Timestamp) -> String {
        let s = self.local(at).rem_euclid(DAY);
        let zone = if self.0.is_empty() { " UTC" } else { "" };
        format!("{:02}:{:02}{zone}", s / 3_600, (s % 3_600) / 60)
    }
}

/// The computer's time zone, from the app: at start, and when it changes. One
/// that makes no sense changes nothing.
pub fn set_clock(stretches: Vec<(Timestamp, i32)>) {
    if let (Some(clock), Ok(mut c)) = (LocalClock::new(stretches), CLOCK.write()) {
        *c = clock;
    }
}

pub(crate) fn clock() -> LocalClock {
    CLOCK.read().map(|c| c.clone()).unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Europe's reset, Wednesday 16 December 2026 at 04:00 UTC.
    const RESET: Timestamp = 1_797_393_600;

    #[test]
    fn an_hour_is_the_players_own() {
        assert_eq!(LocalClock::default().hour(RESET), "04:00 UTC");
        assert_eq!(LocalClock::new(vec![(0, 3_600)]).unwrap().hour(RESET), "05:00");
        let new_york = LocalClock::new(vec![(0, -5 * 3_600)]).unwrap();
        assert_eq!(new_york.hour(RESET), "23:00");
        assert_eq!(crate::reset_stock::weekday(new_york.local(RESET)), 1, "Tuesday evening there");
        assert_eq!(LocalClock::new(vec![(0, 5 * 3_600 + 1_800)]).unwrap().hour(RESET), "09:30", "half hours too");
    }

    #[test]
    fn summer_time_counts_from_its_own_moment() {
        // 28 March 2027, 01:00 UTC: Europe goes one hour ahead.
        let change = 1_806_195_600;
        let c = LocalClock::new(vec![(change, 7_200), (0, 3_600)]).unwrap();
        assert_eq!((c.hour(change - 60), c.hour(change)), ("01:59".into(), "03:00".into()));
        assert_eq!(c.hour(-60), "00:59", "before the first stretch: the first");
    }

    #[test]
    fn a_zone_that_is_none_is_refused() {
        assert_eq!(LocalClock::new(vec![]), None);
        assert_eq!(LocalClock::new(vec![(0, 27 * 3_600)]), None);
        assert_eq!(LocalClock::new(vec![(0, 0); 65]), None);
        assert_eq!(LocalClock::new(vec![(0, 0)]).unwrap().hour(RESET), "04:00", "London in winter: its own hour, no mark");
    }
}
