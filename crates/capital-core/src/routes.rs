//! Farming routes over map points of one zone.
//!
//! Coordinates are map percentages (0–100). The route is a closed loop that
//! visits every point once: nearest-neighbour construction refined with
//! 2-opt, which is fast and within a few percent of optimal for the point
//! counts of a gathering loop. It is purely geometric — it does not know
//! about terrain, water or mobs.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Waypoint {
    pub x: f64,
    pub y: f64,
}

fn dist(a: Waypoint, b: Waypoint) -> f64 {
    ((a.x - b.x).powi(2) + (a.y - b.y).powi(2)).sqrt()
}

/// Returns the visiting order (indices into `points`) of a closed loop
/// starting at `start`.
pub fn plan_loop(points: &[Waypoint], start: usize) -> Vec<usize> {
    let n = points.len();
    if n == 0 {
        return Vec::new();
    }
    let start = start.min(n - 1);
    let mut order = vec![start];
    let mut used = vec![false; n];
    used[start] = true;
    for _ in 1..n {
        let last = points[*order.last().expect("non-empty")];
        let next = (0..n)
            .filter(|i| !used[*i])
            .min_by(|a, b| dist(last, points[*a]).total_cmp(&dist(last, points[*b])))
            .expect("unvisited point exists");
        used[next] = true;
        order.push(next);
    }
    // 2-opt on the closed tour.
    if n >= 4 {
        let mut improved = true;
        let mut guard = 0;
        while improved && guard < 100 {
            improved = false;
            guard += 1;
            for i in 1..n - 1 {
                for j in i + 1..n {
                    let a = points[order[i - 1]];
                    let b = points[order[i]];
                    let c = points[order[j]];
                    let d = points[order[(j + 1) % n]];
                    if dist(a, c) + dist(b, d) + 1e-9 < dist(a, b) + dist(c, d) {
                        order[i..=j].reverse();
                        improved = true;
                    }
                }
            }
        }
    }
    order
}

/// Length of the closed loop in map-percent units.
pub fn loop_length(points: &[Waypoint], order: &[usize]) -> f64 {
    if order.len() < 2 {
        return 0.0;
    }
    order.iter().zip(order.iter().cycle().skip(1)).map(|(a, b)| dist(points[*a], points[*b])).sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn square_loop_is_optimal() {
        let pts = [
            Waypoint { x: 0.0, y: 0.0 },
            Waypoint { x: 10.0, y: 10.0 },
            Waypoint { x: 10.0, y: 0.0 },
            Waypoint { x: 0.0, y: 10.0 },
        ];
        let order = plan_loop(&pts, 0);
        assert_eq!(order.len(), 4);
        assert!((loop_length(&pts, &order) - 40.0).abs() < 1e-9);
    }

    #[test]
    fn degenerate_inputs() {
        assert!(plan_loop(&[], 0).is_empty());
        assert_eq!(plan_loop(&[Waypoint { x: 1.0, y: 1.0 }], 5), vec![0]);
    }

    #[test]
    fn two_opt_removes_crossings() {
        // A zig-zag that nearest neighbour solves with a crossing.
        let pts: Vec<Waypoint> = [(0.0, 0.0), (1.0, 5.0), (2.0, 0.0), (3.0, 5.0), (4.0, 0.0), (5.0, 5.0), (6.0, 0.0), (7.0, 5.0)]
            .iter()
            .map(|(x, y)| Waypoint { x: *x, y: *y })
            .collect();
        let order = plan_loop(&pts, 0);
        let mut sorted = order.clone();
        sorted.sort();
        assert_eq!(sorted, (0..8).collect::<Vec<_>>());
        let naive: Vec<usize> = (0..8).collect();
        assert!(loop_length(&pts, &order) <= loop_length(&pts, &naive));
    }
}

/// What a map is made of, as the game's own map functions say: the base
/// art in tiles and the areas the player's characters explored. Only sizes
/// and the game's file numbers; the images are read from the game installed
/// on the player's computer, never shipped. With it, what the game says of
/// the map: its parent, its kind, the levels it is for, its flight points
/// and its dungeon entrances.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MapArt {
    pub map_id: u32,
    pub name: String,
    pub width: u32,
    pub height: u32,
    pub tile_width: u32,
    pub tile_height: u32,
    /// Texture files of the base art, row by row.
    pub files: Vec<u32>,
    pub overlays: Vec<MapOverlay>,
    /// The map it belongs to (a zone's continent, a continent's world).
    #[serde(default)]
    pub parent: Option<u32>,
    /// The game's map kind: 1 the world, 2 a continent, 3 a zone.
    #[serde(default)]
    pub kind: Option<u8>,
    /// The character levels the zone is for.
    #[serde(default)]
    pub levels: Option<(u32, u32)>,
    #[serde(default)]
    pub flights: Vec<MapLabel>,
    #[serde(default)]
    pub entrances: Vec<MapLabel>,
}

/// A named place on a map, in percent of its width and height: a flight
/// point (with the faction it serves: 1 Horde, 2 Alliance, 0 both) or a
/// dungeon's entrance.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MapLabel {
    pub name: String,
    pub x: f64,
    pub y: f64,
    #[serde(default)]
    pub faction: Option<u8>,
}

/// A place the addon noted as its window opened, where it stands: a
/// trainer, a merchant, an auction house, a bank or a mailbox.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct NotedPlace {
    /// `npc:<creature id>`, or `mail:<map>:<x>:<y>` for a mailbox.
    pub key: String,
    /// `trainer`, `merchant`, `auction`, `bank` or `mail`.
    pub kind: String,
    pub name: String,
    pub npc_id: Option<u32>,
    pub map_id: u32,
    pub x: f64,
    pub y: f64,
    pub zone: String,
    /// The faction of the character who used it.
    pub faction: Option<String>,
    /// For an auction house: `neutral` (Blackwater) or `faction`.
    pub house: Option<String>,
    pub at: i64,
}

/// The game's map kinds.
pub const MAP_WORLD: u8 = 1;
pub const MAP_CONTINENT: u8 = 2;
pub const MAP_ZONE: u8 = 3;

/// An explored area: textures laid from (`x`, `y`) on the map, in tiles of
/// up to 256 pixels.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MapOverlay {
    pub width: u32,
    pub height: u32,
    pub x: i32,
    pub y: i32,
    pub files: Vec<u32>,
}

impl MapArt {
    /// Adds the explored areas of `other` not known yet (another character
    /// explored them); the newer art wins.
    pub fn merge(&mut self, other: &MapArt) {
        for o in &other.overlays {
            if !self.overlays.iter().any(|m| m.files.first() == o.files.first()) {
                self.overlays.push(o.clone());
            }
        }
        // What an older save knew and a newer one does not say.
        self.parent = self.parent.or(other.parent);
        self.kind = self.kind.or(other.kind);
        self.levels = self.levels.or(other.levels);
        if self.flights.is_empty() {
            self.flights = other.flights.clone();
        }
        if self.entrances.is_empty() {
            self.entrances = other.entrances.clone();
        }
    }
}
