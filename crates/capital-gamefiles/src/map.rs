//! A zone's map put together as the game's world map draws it: the base
//! art in tiles, then the areas the player has explored over it.
//!
//! The addon reads both from the game's own map functions
//! (`C_Map.GetMapArtLayers`, `C_Map.GetMapArtLayerTextures` and
//! `C_MapExplorationInfo.GetExploredMapTextures`): sizes, tile sizes and the
//! file numbers of the textures. This module only draws.

use std::collections::HashMap;

use crate::blp::{Image, MAX_SIDE};

/// The base art of a map.
#[derive(Clone, Debug, PartialEq)]
pub struct Layer {
    pub width: u32,
    pub height: u32,
    pub tile_width: u32,
    pub tile_height: u32,
    /// Texture files, row by row.
    pub files: Vec<u32>,
}

/// An explored area: textures of up to 256 × 256 laid in a grid of `wide`
/// × `tall` from (`x`, `y`) on the map.
#[derive(Clone, Debug, PartialEq)]
pub struct Overlay {
    pub width: u32,
    pub height: u32,
    pub x: i32,
    pub y: i32,
    pub wide: u32,
    pub tall: u32,
    pub files: Vec<u32>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct MapArt {
    pub layer: Layer,
    pub overlays: Vec<Overlay>,
}

/// The game's tile size for explored areas.
const TILE: u32 = 256;

impl MapArt {
    /// Every texture the map needs.
    pub fn files(&self) -> Vec<u32> {
        let mut out: Vec<u32> = self.layer.files.iter().chain(self.overlays.iter().flat_map(|o| o.files.iter())).copied().filter(|f| *f > 0).collect();
        out.sort_unstable();
        out.dedup();
        out
    }

    /// Whether the numbers make sense before anything is drawn.
    pub fn valid(&self) -> bool {
        let l = &self.layer;
        l.width > 0 && l.height > 0 && l.width <= MAX_SIDE && l.height <= MAX_SIDE && l.tile_width > 0 && l.tile_height > 0 && l.files.len() <= 1_024
    }
}

/// Draws the map; a texture that is missing leaves its place empty.
pub fn render(art: &MapArt, textures: &HashMap<u32, Image>) -> Image {
    let l = &art.layer;
    let (w, h) = (l.width.clamp(1, MAX_SIDE), l.height.clamp(1, MAX_SIDE));
    let mut canvas = Image::new(w, h);
    let cols = l.width.div_ceil(l.tile_width.max(1)).max(1);
    for (i, file) in l.files.iter().enumerate() {
        let Some(tex) = textures.get(file) else { continue };
        let (c, r) = (i as u32 % cols, i as u32 / cols);
        // A tile fills its cell (the game scales a texture to the tile).
        blit(&mut canvas, tex, (c * l.tile_width) as i64, (r * l.tile_height) as i64, l.tile_width, l.tile_height, tex.width, tex.height);
    }
    for o in &art.overlays {
        if o.wide == 0 || o.tall == 0 {
            continue;
        }
        for j in 0..o.tall {
            for k in 0..o.wide {
                let Some(tex) = o.files.get((j * o.wide + k) as usize).and_then(|f| textures.get(f)) else { continue };
                // The last row and column hold what is left of the area,
                // in a texture rounded up to a power of two.
                let (pw, fw) = edge(o.width, k + 1 == o.wide);
                let (ph, fh) = edge(o.height, j + 1 == o.tall);
                // The part of the texture to use, in its own pixels.
                let sw = ((pw as u64 * tex.width as u64) / fw.max(1) as u64).max(1) as u32;
                let sh = ((ph as u64 * tex.height as u64) / fh.max(1) as u64).max(1) as u32;
                blit(&mut canvas, tex, o.x as i64 + (TILE * k) as i64, o.y as i64 + (TILE * j) as i64, pw, ph, sw.min(tex.width), sh.min(tex.height));
            }
        }
    }
    canvas
}

/// The pixels drawn and the texture's own size for a row or column of an
/// explored area, as the game's map works them out.
fn edge(size: u32, last: bool) -> (u32, u32) {
    if !last {
        return (TILE, TILE);
    }
    let rest = match size % TILE {
        0 => TILE,
        r => r,
    };
    let mut file = 16;
    while file < rest {
        file *= 2;
    }
    (rest, file)
}

/// Draws the top-left `sw` × `sh` pixels of `src` onto `dst` at (`x`, `y`),
/// scaled to `dw` × `dh` (nearest pixel), blending by alpha.
#[allow(clippy::too_many_arguments)]
fn blit(dst: &mut Image, src: &Image, x: i64, y: i64, dw: u32, dh: u32, sw: u32, sh: u32) {
    if dw == 0 || dh == 0 || sw == 0 || sh == 0 || src.width == 0 || src.height == 0 {
        return;
    }
    for ty in 0..dh as i64 {
        let py = y + ty;
        if py < 0 || py >= dst.height as i64 {
            continue;
        }
        let sy = ((ty as u64 * sh as u64) / dh as u64).min(src.height as u64 - 1) as u32;
        for tx in 0..dw as i64 {
            let px = x + tx;
            if px < 0 || px >= dst.width as i64 {
                continue;
            }
            let sx = ((tx as u64 * sw as u64) / dw as u64).min(src.width as u64 - 1) as u32;
            let s = src.pixel(sx, sy);
            let at = (py as usize * dst.width as usize + px as usize) * 4;
            let a = s[3] as u32;
            if a == 255 {
                dst.rgba[at..at + 4].copy_from_slice(&s);
            } else if a > 0 {
                for (c, sc) in s.iter().take(3).enumerate() {
                    let d = dst.rgba[at + c] as u32;
                    dst.rgba[at + c] = ((*sc as u32 * a + d * (255 - a)) / 255) as u8;
                }
                dst.rgba[at + 3] = dst.rgba[at + 3].max(s[3]);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn solid(w: u32, h: u32, px: [u8; 4]) -> Image {
        let mut i = Image::new(w, h);
        for p in i.rgba.chunks_exact_mut(4) {
            p.copy_from_slice(&px);
        }
        i
    }

    #[test]
    fn tiles_in_rows_and_explored_areas_over_them() {
        // A 6 × 3 map in tiles of 4 × 4: two columns, one row (cropped).
        let art = MapArt {
            layer: Layer { width: 6, height: 3, tile_width: 4, tile_height: 4, files: vec![1, 2] },
            overlays: vec![Overlay { width: 2, height: 2, x: 1, y: 1, wide: 1, tall: 1, files: vec![3] }],
        };
        assert_eq!(art.files(), vec![1, 2, 3]);
        let mut tex = HashMap::new();
        tex.insert(1, solid(4, 4, [255, 0, 0, 255]));
        tex.insert(2, solid(4, 4, [0, 0, 255, 255]));
        // The overlay's texture is 16 × 16 (the smallest power of two): only
        // its top-left 2 × 2 is drawn.
        let mut o = solid(16, 16, [0, 0, 0, 0]);
        for y in 0..2 {
            for x in 0..2 {
                let at = (y * 16 + x) * 4;
                o.rgba[at..at + 4].copy_from_slice(&[0, 255, 0, 255]);
            }
        }
        tex.insert(3, o);
        let img = render(&art, &tex);
        assert_eq!((img.width, img.height), (6, 3));
        assert_eq!(img.pixel(0, 0), [255, 0, 0, 255], "first tile");
        assert_eq!(img.pixel(5, 0), [0, 0, 255, 255], "second tile, cropped to the map");
        assert_eq!(img.pixel(1, 1), [0, 255, 0, 255], "the explored area on top");
        assert_eq!(img.pixel(2, 2), [0, 255, 0, 255]);
        assert_eq!(img.pixel(3, 1), [255, 0, 0, 255], "and nothing past it");
    }

    #[test]
    fn missing_textures_and_odd_numbers_draw_what_they_can() {
        let art = MapArt { layer: Layer { width: 4, height: 4, tile_width: 4, tile_height: 4, files: vec![9] }, overlays: vec![Overlay { width: 300, height: 10, x: -5, y: 2, wide: 2, tall: 1, files: vec![8] }] };
        let img = render(&art, &HashMap::new());
        assert_eq!(img.pixel(0, 0), [0, 0, 0, 0]);
        let bad = MapArt { layer: Layer { width: 100_000, height: 1, tile_width: 0, tile_height: 1, files: vec![] }, overlays: vec![] };
        assert!(!bad.valid());
    }
}
